# Maya 2027 on Linux via Distrobox (Fedora Silverblue, Arch, Ubuntu, and others)

How to run Autodesk Maya 2027 inside a Rocky Linux 9 distrobox, with Maya kept in its own home folder. Tested on Fedora Silverblue (GNOME, Wayland) with an AMD Radeon iGPU (Mesa/radeonsi), Maya 2027.2 and a Rocky 9.8 container, Oct 2026. Other host distros should work the same from step 2 on.

> Maya officially supports only RHEL/Rocky 8.10 and 9.7, hence the container. Autodesk won't support this setup. You still need a Maya license and sign in with your normal Autodesk account.

**How it works:** distrobox runs Rocky Linux on top of your system, sharing your display, user and files. The container runs systemd because Maya's licensing service needs it. [`maya-launch`](maya-launch) starts Maya through XWayland, because Maya's viewport and Autodesk's sign-in don't work on native Wayland.

**Using this guide:**
- Each code block starts with `# On the host` (your normal terminal) or `# Inside the container` (run `distrobox enter maya` first; `exit` gets you out).
- Paste blocks whole with Ctrl+Shift+V, unless the line above says otherwise. Run `sudo -v` first so the password prompt doesn't eat the pasted lines. Nothing shows as you type your password.
- The guide names the container `maya` and uses `~/distrobox/maya-home` as its home folder. You can change both, but do it everywhere.

---

## 1. Host prerequisites

You need distrobox plus podman (or docker). Some distros, such as Bazzite, already include them.

**Run only the line for your distro.**
```bash
# On the host
rpm-ostree install distrobox           # Fedora Silverblue / Atomic desktops (then reboot)
sudo dnf install distrobox podman      # Fedora Workstation
sudo pacman -S distrobox podman        # Arch / CachyOS
sudo apt install distrobox podman      # Ubuntu 24.04+ / Debian 13+ / Mint 22+
```

On older Ubuntu, Debian or Mint, the distrobox package is missing or too old. Use [distrobox's own installer](https://github.com/89luca89/distrobox#installation) instead.

Not tested here, but reported by a forum user:
- **NVIDIA (Arch/CachyOS):** they had to install the NVIDIA container toolkit and regenerate its CDI config before the container could see the GPU. Bazzite ships this preconfigured. On Btrfs, they also needed `fuse-overlayfs` for podman.
- **Mint:** it blocked the container's display access until they used `xhost` and `QT_QPA_PLATFORM=xcb`, which `maya-launch` does for you.

If you get it working on another distro or desktop, please open an issue with what you changed.

---

## 2. Create the container

**NVIDIA only:** add `--nvidia \` on its own line after `--init \`. AMD and Intel need nothing extra.

<!-- ci:create -->
```bash
# On the host
distrobox create \
  --name maya \
  --image docker.io/rockylinux/rockylinux:9-ubi-init \
  --init \
  --home ~/distrobox/maya-home

distrobox enter maya
```

The last line puts you inside the container. There, `~` is the Maya home, which keeps Maya's files out of your real home. Your real home is still mounted, so this is tidiness, not isolation. Use full paths when you mean your real home.

---

## 3. Dependencies

Autodesk's documented list, plus extras that turned out to be missing. This takes a few minutes.

<!-- ci:deps -->
```bash
# Inside the container
sudo dnf install -y epel-release
sudo dnf config-manager --set-enabled crb
sudo dnf upgrade -y

sudo dnf install -y \
  audiofile compat-openssl11 gtk2 libffi libmng libglvnd-opengl libpng15 libpq libXp \
  mesa-libGLU mesa-dri-drivers glx-utils \
  xcb-util-cursor xcb-util-wm xcb-util-image xcb-util-keysyms xcb-util-renderutil \
  xorg-x11-fonts-ISO8859-1-75dpi xorg-x11-fonts-ISO8859-1-100dpi \
  firefox glibc-langpack-en \
  webkit2gtk3 libXpm libxkbfile libxkbcommon-x11 \
  xdg-utils xorg-x11-xauth

# Installed by path because package names vary
sudo dnf install -y /usr/bin/xhost /usr/bin/xset /usr/bin/mkfontdir
```

"systemd shutdown inhibition lock" warnings are harmless.

---

## 4. Install Maya 2027 from the RPMs

Download the Linux installer from your Autodesk account, extract it somewhere under the Maya home (e.g. `~/installer/`), and `cd` into its `Packages` folder. Run everything in this step from there, in the same terminal. Skip `FlowMaya/`, `FlowService/` and `flowretopology/` unless you use Autodesk Flow.

**Licensing, sign-in (Identity Manager) and the crash reporter.** Two Identity Manager versions ship; this uses the newer one in `AdskIdentityManager/`, not the copy in `Licensing/`.

```bash
# Inside the container, in the installer's Packages folder
sudo dnf install -y ./Licensing/adsklicensing*.rpm \
                    ./Licensing/adskflexnetserverIPV6*.rpm \
                    ./AdskIdentityManager/adskidentitymanager*.rpm
sudo systemctl enable --now adsklicensing
systemctl status adsklicensing --no-pager     # should be active (running)
sudo dnf install -y ./CER/autodesk.cer.service-*.rpm
```

**The ADP SDK** is a zip, not an RPM. Find its install folder first:

```bash
# Inside the container, in the installer's Packages folder
ADP_DIR=$(grep -o 'installLocation="[^"]*"' AdpSdk/pkg.adp-desktop-sdk.xml | cut -d'"' -f2)
echo "$ADP_DIR"    # e.g. /opt/Autodesk/AdpDesktopSDK/6.4.14.18
```

That should print exactly one path. If not, find the SDK's `installLocation` in the XML and set it yourself (`ADP_DIR=/opt/Autodesk/...`). Then:

```bash
# Inside the container, in the installer's Packages folder
sudo chmod +x AdpSdk/InstallCustomAction
sudo ./AdpSdk/InstallCustomAction action=pre
sudo mkdir -p "$ADP_DIR"
sudo unzip -o AdpSdk/adp-desktop-sdk.zip -d "$ADP_DIR"
sudo ./AdpSdk/InstallCustomAction action=post
```

**Maya**, plus the fonts the licensing installer couldn't put in the read-only `/usr/local/share/fonts`:

```bash
# Inside the container, in the installer's Packages folder
sudo dnf install -y ./Maya2027_64-*.rpm

mkdir -p ~/.local/share/fonts/ArtifaktElement
cp /opt/Autodesk/AdskLicensing/*/AdskLicensingService/res/fonts/* ~/.local/share/fonts/ArtifaktElement/
fc-cache -f ~/.local/share/fonts
```

**Optional plugins.** Edit first: remove any you don't want.

```bash
# Inside the container, in the installer's Packages folder
sudo dnf install -y ./Bifrost2027-*.rpm ./MayaUSD2027-*.rpm ./LookdevX-*.rpm ./AdobeSubstance3DforMaya-*.rpm
```

**Arnold (optional)** has its own installer, which asks a few questions. Without a supported NVIDIA GPU it renders on the CPU, which is slow on laptops.

```bash
# Inside the container, in the installer's Packages folder
sudo ./unix_installer.sh
```

---

## 5. Set the license method

The RPMs register Maya without a license method, which causes `ADLSDK_STATUS_LICENSE_CHECKOUT_ERROR`. This sets it to sign-in (user) licensing:

```bash
# Inside the container
sudo /opt/Autodesk/AdskLicensing/Current/helper/AdskLicensingInstHelper change \
  -pk 657S1 -pv 2027.0.0.F -lm USER

/opt/Autodesk/AdskLicensing/Current/helper/AdskLicensingInstHelper list   # should show "lic_method": 4
sudo systemctl restart adsklicensing
```

`657S1` and `2027.0.0.F` are Maya 2027's product key and version. For another version, use `def_prod_key` and `def_prod_ver` from the `MAYA` entry in the `list` output.

---

## 6. Default browser + Identity Manager handler

Signing in opens Firefox inside the container. This doesn't change your host's browser.

```bash
# Inside the container
mkdir -p ~/.config
cat > ~/.config/mimeapps.list <<'END'
[Default Applications]
x-scheme-handler/http=firefox.desktop
x-scheme-handler/https=firefox.desktop
text/html=firefox.desktop
END
xdg-settings set default-web-browser firefox.desktop 2>/dev/null
xdg-mime query default x-scheme-handler/https    # firefox.desktop

/opt/Autodesk/AdskIdentityManager/Current/AdskIdentityManager --register
```

If the last command can't open a display, start `maya-launch` once (step 7), then run it again with `XAUTHORITY=~/.maya-xauthority` in front.

---

## 7. Launch Maya with `maya-launch`

Always start Maya with [`maya-launch`](maya-launch). It gives the container access to your display (which changes at every login), hides Wayland, sets an English locale and waits for the licensing service.

```bash
# Inside the container
curl -fLo ~/maya-launch https://raw.githubusercontent.com/chaezuha/maya-linux-distrobox/main/maya-launch
sudo install -m 755 ~/maya-launch /usr/local/bin/maya-launch
maya-launch
```

Once it has run, check from another terminal that Maya can use your GPU:

```bash
# Inside the container
XAUTHORITY=~/.maya-xauthority glxinfo -B | grep -i renderer
```

This should name your GPU, e.g. `AMD ... (radeonsi ...)`. `llvmpipe` means software rendering, so something is wrong. Integrated GPUs are fine for modeling and learning, but heavy scenes and XGen will be slow.

From now on, start Maya from a host terminal with `distrobox enter maya -- maya-launch`, or add a launcher (step 8). When you're done, `distrobox stop maya` on the host stops the container and the licensing service.

---

## 8. (Optional) Launchers on the host

**App-grid icon.** This puts a `.desktop` file in your host's `~/.local/share/applications`:

```bash
# Inside the container
sudo cp /usr/autodesk/maya2027/desktop/Autodesk-Maya.desktop /usr/share/applications/maya2027.desktop
sudo sed -i 's|^Exec=.*|Exec=/usr/local/bin/maya-launch %F|' /usr/share/applications/maya2027.desktop
distrobox-export --app /usr/share/applications/maya2027.desktop --enter-flags "--no-tty"
```

`--no-tty` lets `maya-launch` see that it has no terminal and write its log on distrobox 2.0. If the desktop file isn't at that path, find it with `rpm -ql $(rpm -qa | grep -i '^Maya') | grep desktop`.

**`maya-launch` command.** This puts it in your real home's `~/.local/bin`:

```bash
# Inside the container
distrobox-export --bin /usr/local/bin/maya-launch --export-path "$DISTROBOX_HOST_HOME/.local/bin"
```

---

## 9. (Optional) Legacy X font warnings

Errors like `// Error: Failed trying to load font : -*-helvetica-bold-r-normal-...` are cosmetic and safe to ignore. XWayland runs on the host and can't see the container's fonts. To silence them, copy the fonts into the Maya home, where `maya-launch` picks them up at the next launch:

```bash
# Inside the container
mkdir -p ~/x11fonts
cp -r /usr/share/X11/fonts/75dpi /usr/share/X11/fonts/100dpi ~/x11fonts/
for d in ~/x11fonts/*; do mkfontdir "$d"; done
```

If the font folders aren't at that path, run `rpm -ql xorg-x11-fonts-ISO8859-1-75dpi | head`.

---

## 10. Uninstalling everything

**Back up your projects first.** They're in `~/distrobox/maya-home/maya/projects` on the host by default.

If you made launchers in step 8, remove them. **Edit first:** keep only the lines for launchers you made.
```bash
# On the host
distrobox enter maya -- distrobox-export --app /usr/share/applications/maya2027.desktop --delete
distrobox enter maya -- distrobox-export --bin /usr/local/bin/maya-launch --export-path "$HOME/.local/bin" --delete
```

Then remove the container, which deletes Maya and everything installed in it:

```bash
# On the host
distrobox stop maya
distrobox rm maya
podman rmi docker.io/rockylinux/rockylinux:9-ubi-init    # optional: frees disk space
```

This keeps the Maya home folder. To delete it too, use `distrobox rm --rm-home maya` instead. **It asks before deleting the folder, but in distrobox 2.0 just pressing Enter means yes** (in 1.x it meant no).

Apart from distrobox and podman, nothing was installed on the host.

---

## Troubleshooting

| Symptom | Fix |
|---|---|
| App icon does nothing | Read `~/.maya-launch.log` in the Maya home, or run `maya-launch` in a terminal inside the container |
| `maya-launch: no X cookie found that opens :0` | See [X cookie by hand](#x-cookie-by-hand) |
| `maya-launch: cannot create/write/replace ...` | The Maya home isn't writable; check its permissions |
| `maya-launch: warning: licensing service isn't running` | `sudo systemctl restart adsklicensing`, then check `systemctl status adsklicensing` |
| `Authorization required, but no authorization protocol specified` or `unable to open display :0` | Launch with `maya-launch`. For other programs, run it once, then `export XAUTHORITY=~/.maya-xauthority` |
| `xauth: timeout in locking authority file` | `rm -f ~/.Xauthority-c ~/.Xauthority-l` (use the file name from the message) |
| Black viewport (Maya 2025+ on Wayland) | Launch with `maya-launch`, which sets `QT_QPA_PLATFORM=xcb` |
| `Can not load RPM file: ./adsklicensing*.rpm` | Maya 2027 keeps them in `Licensing/` and `AdskIdentityManager/` subfolders |
| `mkdir: cannot create '/usr/local/share/fonts/...': Read-only` | Harmless; step 4 copies the fonts to `~/.local/share/fonts` |
| `No help topic for ...AdskLicensingInstHelper` | Use `Current/` instead of `*` in the path |
| `error while loading shared libraries: libXxx.so` | `dnf provides '*/libXxx.so*'`, then install it. See [Missing libraries](#missing-libraries) |
| `ADLSDK_STATUS_LICENSE_CHECKOUT_ERROR` | Check `/usr/tmp/MayaCLM-<date>.log` for the IDSDK code |
| ...with no `lic_method` in `list` | Step 5 |
| ...with `IDSDK 3029: display server not supported` | The Identity Manager refuses Wayland. Launch with `maya-launch`, then `pkill -f AdskIdentityManager; pkill -f AdskLicensingAgent` |
| ...with `IDSDK 3074: No default web browser is set` | Step 6 |
| Helvetica font errors in Script Editor | Cosmetic. Ignore, or step 9 |
| ...still there after step 9 | Relaunch, then check that `xset q` lists `x11fonts` |
| `bad font path element` | A font folder is missing its `fonts.dir` index. Rerun the `mkfontdir` loop in step 9 |
| Graph Editor not redrawing until mouse leaves | Known XWayland quirk |

Useful logs:
- `/usr/tmp/MayaCLM-<date>.log`: license checkout errors (IDSDK codes)
- `~/.local/share/Autodesk/Identity Services/Log/IdServices.log`: sign-in / Identity Manager
- `/var/opt/Autodesk/AdskLicensingService/Log/AdskLicensingService.log`: licensing service

To check what environment the Identity Manager actually got:

```bash
# Inside the container
for p in $(pgrep -f AdskIdentityManager); do echo "== $p"; tr '\0' '\n' < /proc/$p/environ | grep -E 'WAYLAND|XDG_SESSION_TYPE|^DISPLAY|XAUTHORITY'; done
```

### Missing libraries

Maya bundles its own Qt, Python and so on, so its lib folder has to be on the path or you get false alarms:

```bash
# Inside the container
ldd /usr/autodesk/maya2027/bin/maya.bin | grep "not found"
LD_LIBRARY_PATH=/usr/autodesk/maya2027/lib find /usr/autodesk/maya2027/lib -name '*.so*' -exec ldd {} \; 2>/dev/null | grep "not found" | sort -u
```

Leftovers like Graphviz (`libcgraph`, `libgvc`), `libpng12` and `libgs.so.8` are only used by optional plugins. Maya starts without them.

### X cookie by hand

To open windows, the container needs your desktop's X cookie, a key that changes at every login. `maya-launch` looks for it where GNOME, KDE and X11 sessions keep it. If it can't find yours, run this on the host:

```bash
# On the host
echo $XAUTHORITY      # GNOME: /run/user/1000/.mutter-Xwaylandauth.AB12CD
```

Then give that path to `maya-launch`:

```bash
# Inside the container
XAUTHORITY=/run/user/1000/.mutter-Xwaylandauth.AB12CD maya-launch    # your path
```

<details>
<summary>Still failing? Add the key and launch Maya without the script</summary>

List the keys in the cookie file. **Edit first:** set `COOKIE` to your path. If the file isn't there, put `/run/host` in front.
```bash
# Inside the container
COOKIE=/run/user/$(id -u)/.mutter-Xwaylandauth.AB12CD
xauth -i -f "$COOKIE" list
echo $DISPLAY
```

Each line is `<host>/unix:<display>  <protocol>  <key>`. Pick one whose display number matches `$DISPLAY` (usually `:0`), preferably with your host's name. **Edit first:** set `KEY` to its third column.
```bash
# Inside the container
KEY=3f2a9c...
xauth -f ~/.maya-xauthority add "$DISPLAY" MIT-MAGIC-COOKIE-1 "$KEY"
export XAUTHORITY=~/.maya-xauthority
xhost +si:localuser:$USER        # prints "...being added"; if it fails, try another line's key
```

Then, in the same terminal:
```bash
# Inside the container
unset WAYLAND_DISPLAY QT_QPA_PLATFORMTHEME QT_STYLE_OVERRIDE QT_PLUGIN_PATH QML2_IMPORT_PATH PYTHONHOME
export XDG_SESSION_TYPE=x11 QT_QPA_PLATFORM=xcb LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8
/usr/autodesk/maya2027/bin/maya
```

</details>

---

## FAQ

**Can I run Maya on Ubuntu, Arch, Mint or Fedora?** Yes, on any distro that has distrobox, though only Fedora Silverblue is tested with Maya itself.

**Does it work with NVIDIA?** Probably, with `--nvidia` (step 2), but it isn't tested here. See step 1 for what one user needed.

**Does this work for Maya 2025 or 2026?** Not tested. The approach should carry over, but folder names, package layout and the product key differ. Run `MAYA_VERSION=2026 maya-launch`, or change `2027` on the script's last line.

**Does it change my host system?** Only distrobox and podman get installed. Launchers (step 8) are optional.

**What do the automated tests cover?** Steps 2 and 3 and `maya-launch`, weekly, on distrobox 1.8 and the latest release. Installing Maya, licensing and the GPU aren't covered.

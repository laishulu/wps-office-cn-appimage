{
  description = "WPS Office CN Native FHS AppImage Build Configuration";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/7fd4004d0511991fff3a0524856a9be09e28c5f0";
  };

  outputs = { self, nixpkgs }:
    let
      system = "x86_64-linux";
      pkgs = import nixpkgs {
        inherit system;
        config.allowUnfree = true;
      };

      wpsConfig = {
        version = "12.1.2.30327";
        url = "https://wps-linux-personal.wpscdn.cn/wps/download/ep/Linux2023/30327/wps-office_12.1.2.30327.AK.preread.sw.Personal_873350_amd64.deb";
        hash = "sha256-ezslrLVfZkcZgeKISZDCNQE/6wlyFOgzgV62zBnpiL4=";
      };

      debFile =
        if pkgs.lib.hasPrefix "https://wps-linux-personal.wpscdn.cn" wpsConfig.url then
          pkgs.runCommandLocal "wps-office-${wpsConfig.version}.deb"
            {
              outputHashAlgo = if pkgs.lib.hasPrefix "sha512-" wpsConfig.hash then "sha512" else "sha256";
              outputHash = wpsConfig.hash;
              nativeBuildInputs = [ pkgs.curl pkgs.coreutils ];
              impureEnvVars = pkgs.lib.fetchers.proxyImpureEnvVars;
              SSL_CERT_FILE = "${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt";
            }
            ''
              readonly SECURITY_KEY="7f8faaaa468174dc1c9cd62e5f218a5b"
              uri="${pkgs.lib.removePrefix "https://wps-linux-personal.wpscdn.cn" wpsConfig.url}"
              timestamp10=$(date '+%s')
              md5hash=($(printf '%s' "$SECURITY_KEY$uri$timestamp10" | md5sum))

              curl -fSL --retry 3 --retry-delay 3 \
                "${wpsConfig.url}?t=$timestamp10&k=$md5hash" > $out
            ''
        else
          pkgs.fetchurl {
            url = wpsConfig.url;
            hash = wpsConfig.hash;
          };

      appimageRuntime = pkgs.fetchurl {
        url = "https://github.com/AppImage/type2-runtime/releases/latest/download/runtime-x86_64";
        hash = "sha256-YXqncxTVfIuOT66cPws1r3sw1VKctp6Y9k+SUQ7ZikY=";
      };

      appimagetool = pkgs.fetchurl {
        url = "https://github.com/AppImage/appimagetool/releases/latest/download/appimagetool-x86_64.AppImage";
        hash = "sha256-6MEWnEr2bDGE1+4RBxPUvgS+/mcfo1jiwVke6EBVOwM=";
      };

      appimage = pkgs.stdenvNoCC.mkDerivation {
        pname = "wps-office-cn-appimage";
        version = wpsConfig.version;
        src = debFile;

        nativeBuildInputs = with pkgs; [
          binutils
          gnutar
          xz
          patchelf
          file
          zsync
        ];

        # Disable automatic patchelf and strip to keep native FHS dynamic linking
        dontPatchELF = true;
        dontStrip = true;

        unpackPhase = ''
          runHook preUnpack
          ar x $src
          tar -xf data.tar.xz
          runHook postUnpack
        '';

        installPhase = ''
          runHook preInstall

          mkdir -p AppDir/opt/kingsoft/wps-office AppDir/usr/bin AppDir/usr/share AppDir/etc

          # 1. Copy core office binaries
          cp -r opt/kingsoft/wps-office/office6 AppDir/opt/kingsoft/wps-office/

          # Ensure normal writable permissions inside AppDir (avoids Nix 0444 read-only inheritance)
          chmod -R u+w AppDir

          # Remove obsolete bundled libraries to prevent conflicts with host graphics/glibc
          rm -f AppDir/opt/kingsoft/wps-office/office6/libstdc++.so* || true
          rm -f AppDir/opt/kingsoft/wps-office/office6/libjpeg.so* || true
          rm -f AppDir/opt/kingsoft/wps-office/office6/libbz2.so* || true
          rm -f AppDir/opt/kingsoft/wps-office/office6/libpeony-wpsprint-menu-plugin.so* || true

          # Ensure libcef.so explicitly records libudev.so.1 as a needed dependency
          if [ -f AppDir/opt/kingsoft/wps-office/office6/addons/cef/libcef.so ]; then
            patchelf --add-needed libudev.so.1 AppDir/opt/kingsoft/wps-office/office6/addons/cef/libcef.so || true
          fi

          # 2. Copy and patch launcher scripts
          cp -r usr/bin/* AppDir/usr/bin/
          rm -f AppDir/usr/bin/misc || true
          chmod -R u+w AppDir/usr/bin

          for script in AppDir/usr/bin/*; do
            if [ -f "$script" ]; then
              # Point installation path to AppImage runtime mount root
              sed -i "s|/opt/kingsoft/wps-office|\''${APPDIR}/opt/kingsoft/wps-office|g" "$script"

              # Honour XDG_CONFIG_HOME the same way WPS itself does
              sed -i 's|''${HOME}/\.config|''${XDG_CONFIG_HOME:-$HOME/.config}|g' "$script"

              # Prevent the upstream wrapper from dropping external LD_LIBRARY_PATH entries
              sed -i 's|export LD_LIBRARY_PATH=\([^$].*\)|export LD_LIBRARY_PATH=\1:$LD_LIBRARY_PATH|g' "$script"
              sed -i 's|LD_LIBRARY_PATH=\([^$].*\)|LD_LIBRARY_PATH=\1:$LD_LIBRARY_PATH|g' "$script"

              # Remove stdout/stderr redirection for easier diagnosis
              sed -i 's|> /dev/null 2>&1||g' "$script"
              sed -i 's|&> /dev/null||g' "$script"

              # Use env bash instead of a hardcoded /bin/bash path
              sed -i '1s|^#!/bin/bash$|#!/usr/bin/env bash|' "$script"
              chmod 0755 "$script"
            fi
          done

          # 3. Copy desktop, icons, and MIME assets
          cp -r usr/share/* AppDir/usr/share/
          cp -r etc/* AppDir/etc/ 2>/dev/null || true

          # Normalize permissions for desktop entries, icons, and shared assets
          find AppDir/usr/share -type d -exec chmod 0755 {} +
          find AppDir/usr/share -type f -exec chmod 0644 {} +

          # Add standard Office category to desktop entry if missing
          sed -i 's|^Categories=.*|&Office;|' AppDir/usr/share/applications/wps-office-prometheus.desktop
          chmod 0644 AppDir/usr/share/applications/wps-office-prometheus.desktop

          # 4. Create AppDir root specifications (copy .desktop directly instead of symlinking)
          cp -p AppDir/usr/share/applications/wps-office-prometheus.desktop AppDir/wps-office-prometheus.desktop
          ln -sf usr/share/icons/hicolor/scalable/apps/wps-office2023-kprometheus.svg AppDir/wps-office2023-kprometheus.svg
          ln -sf wps-office2023-kprometheus.svg AppDir/.DirIcon

          # 5. Create AppRun entrypoint
          cat << 'EOF' > AppDir/AppRun
          #!/usr/bin/env bash
          set -u

          APPDIR="''${APPDIR:-$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)}"
          APPDIR="$(CDPATH= cd -- "$APPDIR" && pwd -P)"
          export APPDIR
          INVOKED_NAME="$(basename -- "''${ARGV0:-$0}")"

          WPS_BASE="$APPDIR/opt/kingsoft/wps-office"
          WPS_OPT="$WPS_BASE/office6"
          CEF_DIR="$WPS_OPT/addons/cef"

          # Remember the original session before WPS's X11 path rewrites it.
          WPS_ORIG_SESSION_TYPE="''${XDG_SESSION_TYPE:-}"
          WPS_ORIG_WAYLAND_DISPLAY="''${WAYLAND_DISPLAY:-}"
          WPS_WAYLAND_SESSION=0
          if [ "$WPS_ORIG_SESSION_TYPE" = "wayland" ] || [ -n "$WPS_ORIG_WAYLAND_DISPLAY" ]; then
            WPS_WAYLAND_SESSION=1
          fi

          # --- Qt platform selection -------------------------------------------------
          # WPS bundles Qt 5.12 with only xcb/skia platform plugins, so it normally has
          # to run through X11/XWayland. Auto-detect a future bundled Wayland plugin so
          # the launcher keeps working if WPS starts shipping one.
          wps_wayland_plugin_present() {
            [ -f "$WPS_OPT/qt/plugins/platforms/libqwayland-generic.so" ] &&
              [ -f "$WPS_OPT/libQt5WaylandClientKso.so.5" ]
          }

          wps_wayland_socket_present() {
            [ -n "$WPS_ORIG_WAYLAND_DISPLAY" ] || return 1
            [ -n "''${XDG_RUNTIME_DIR:-}" ] || return 1
            local socket
            case "$WPS_ORIG_WAYLAND_DISPLAY" in
              /*) socket="$WPS_ORIG_WAYLAND_DISPLAY" ;;
              *) socket="$XDG_RUNTIME_DIR/$WPS_ORIG_WAYLAND_DISPLAY" ;;
            esac
            [ -S "$socket" ]
          }

          # QT_QPA_PLATFORM may be a fallback list such as "wayland;xcb"
          # (common on NixOS/Hyprland). Do not compare it as a single value:
          # a list containing wayland should prefer native Wayland when it is
          # actually usable.
          wps_auto_platform() {
            if [ "$WPS_WAYLAND_SESSION" = 1 ] && wps_wayland_socket_present && wps_wayland_plugin_present; then
              printf '%s\n' wayland
            else
              printf '%s\n' xcb
            fi
          }

          wps_parse_platform() {
            case "$1" in
              wayland|wayland-egl) printf '%s\n' wayland ;;
              xcb|x11|xcb-egl) printf '%s\n' xcb ;;
              auto|"") wps_auto_platform ;;
              *wayland*) wps_auto_platform ;;
              *xcb*|*x11*) printf '%s\n' xcb ;;
              *) printf '%s\n' xcb ;;
            esac
          }

          if [ -n "''${WPS_QPA_PLATFORM:-}" ]; then
            platform="$(wps_parse_platform "$WPS_QPA_PLATFORM")"
          else
            platform="$(wps_parse_platform "''${QT_QPA_PLATFORM:-auto}")"
          fi
          if [ "$platform" = "wayland" ] && ! wps_wayland_plugin_present; then
            echo "wps-office-cn-appimage: bundled Qt Wayland platform plugin is missing; falling back to xcb" >&2
            platform=xcb
          fi

          # --- HiDPI -----------------------------------------------------------------
          # WPS's themed UI is sized from Qt's logical DPI (kso_qt style dpiScaled), and
          # its embedded CEF is passed --force-device-scale-factor = logicalDotsPerInch
          # / 96. WPS therefore does not follow QT_SCALE_FACTOR; raising QT_FONT_DPI to
          # 96 * scale scales both the WPS UI and embedded web content. Detection must
          # run before XDG_SESSION_TYPE/WAYLAND_DISPLAY are rewritten for the xcb path.
          wps_scale_is_number() {
            case "''${1:-}" in
              ""|*[!0-9.]*|*.*.*|.*) return 1 ;;
              *[0-9]*) return 0 ;;
              *) return 1 ;;
            esac
          }

          wps_scale_usable() {
            wps_scale_is_number "''${1:-}" || return 1
            awk -v s="$1" 'BEGIN { exit !(s > 1.0) }'
          }

          wps_hyprland_monitor_scale() {
            hyprctl monitors 2>/dev/null | awk '
              /^Monitor / {
                if (have) {
                  if (focused && focused_scale == "") focused_scale = scale
                  else if (first_scale == "" && scale != "") first_scale = scale
                }
                have = 1; scale = ""; focused = 0; next
              }
              /^[[:space:]]*scale:/ { scale = $2 }
              /^[[:space:]]*focused:/ { focused = ($2 == "yes") }
              END {
                if (have) {
                  if (focused && focused_scale == "") focused_scale = scale
                  else if (first_scale == "" && scale != "") first_scale = scale
                }
                if (focused_scale != "") print focused_scale
                else if (first_scale != "") print first_scale
              }
            '
          }

          wps_auto_scale() {
            local zero="" scale="" gdk=""
            case "''${GDK_SCALE:-}" in
              "") : ;;
              *) if wps_scale_usable "''${GDK_SCALE:-}"; then gdk="$GDK_SCALE"; fi ;;
            esac

            if [ -n "''${HYPRLAND_INSTANCE_SIGNATURE:-}" ] && command -v hyprctl >/dev/null 2>&1; then
              zero="$(hyprctl getoption xwayland:force_zero_scaling 2>/dev/null | awk '/^bool:/ { print $2; exit }')"
              if [ "$zero" = "true" ]; then
                scale="$(wps_hyprland_monitor_scale)"
                if [ -n "$scale" ]; then
                  if wps_scale_usable "$scale"; then printf '%s\n' "$scale"; fi
                  return 0
                fi
                # hyprctl could not tell us the monitor scale; use GDK_SCALE if present.
                [ -n "$gdk" ] && printf '%s\n' "$gdk"
                return 0
              fi
              if [ "$zero" = "false" ]; then
                return 0
              fi
              # Unknown option value: fall through to the session-type logic.
            fi

            if [ "$WPS_WAYLAND_SESSION" = 1 ]; then
              # GNOME/KDE/Sway and other Wayland compositors scale XWayland windows
              # themselves. Only Hyprland (above) can leave them unscaled; do not apply
              # GDK_SCALE blindly or XWayland windows get scaled twice.
              case "''${HYPRLAND_INSTANCE_SIGNATURE:-}" in
                "") return 0 ;;
                *) [ -n "$gdk" ] && printf '%s\n' "$gdk"; return 0 ;;
              esac
            fi

            # Pure X11: no compositor scaling. Match GTK scale if it is configured;
            # otherwise WPS picks up Xft.dpi / Qt's own DPI by itself.
            [ -n "$gdk" ] && printf '%s\n' "$gdk"
            return 0
          }

          # WPS ignores QT_SCALE_FACTOR / QT_SCREEN_SCALE_FACTORS /
          # QT_AUTO_SCREEN_SCALE_FACTOR for its themed UI and CEF (verified:
          # setting them does not change window geometry or the CEF scale
          # factor). Only QT_FONT_DPI is effective, so only that variable
          # hands scaling control to the user.
          if [ "$platform" = "xcb" ] && [ -z "''${QT_FONT_DPI:-}" ]; then
            WPS_SCALE_REQUEST="''${WPS_UI_SCALE:-''${WPS_SCALE:-}}"
            WPS_DETECTED_SCALE=""
            case "$WPS_SCALE_REQUEST" in
              off|0)
                ;;
              auto|auto-dpi|"")
                WPS_DETECTED_SCALE="$(wps_auto_scale)"
                ;;
              *)
                if wps_scale_usable "$WPS_SCALE_REQUEST"; then
                  WPS_DETECTED_SCALE="$WPS_SCALE_REQUEST"
                elif wps_scale_is_number "$WPS_SCALE_REQUEST"; then
                  : # <= 1: explicit "do not scale"
                else
                  echo "wps-office-cn-appimage: ignoring invalid WPS_UI_SCALE='$WPS_SCALE_REQUEST'" >&2
                fi
                ;;
            esac
            if [ -n "$WPS_DETECTED_SCALE" ]; then
              export QT_FONT_DPI="$(awk -v s="$WPS_DETECTED_SCALE" 'BEGIN { printf "%d", 96 * s + 0.5 }')"
            fi
          fi

          if [ "$platform" = "xcb" ]; then
            export QT_QPA_PLATFORM="xcb"
            export GDK_BACKEND="x11"
            # WPS otherwise probes (and fails to load) the missing Wayland platform
            # plugin in the main process and its helpers.
            export XDG_SESSION_TYPE="x11"
            unset WAYLAND_DISPLAY
          else
            export QT_QPA_PLATFORM="wayland"
            export XDG_SESSION_TYPE="wayland"
          fi

          # Launches from systemd services or some desktop files may omit the
          # session bus address; the fcitx5 plugin needs it to reach the daemon.
          if [ -z "''${DBUS_SESSION_BUS_ADDRESS:-}" ] && [ -n "''${XDG_RUNTIME_DIR:-}" ] && [ -S "$XDG_RUNTIME_DIR/bus" ]; then
            export DBUS_SESSION_BUS_ADDRESS="unix:path=$XDG_RUNTIME_DIR/bus"
          fi

          # --- Input method ----------------------------------------------------------
          # WPS bundles libfcitxplatforminputcontextplugin.so in its own Qt plugin
          # directory. That plugin (fcitx-qt5 based) registers both the "fcitx" and
          # "fcitx5" keys, accepts both in create(), and talks to fcitx5 through the
          # org.freedesktop.portal.Fcitx portal/fcitx4 D-Bus frontends, so no extra
          # fcitx5-qt plugin is needed and there is no fcitx4/fcitx5 key conflict.
          wps_fcitx5_running() {
            if command -v pgrep >/dev/null 2>&1 &&
              # Match the full command line: Nix/distro wrappers may be named
              # .fcitx5-wrapped. Restrict to the current user.
              pgrep -u "$(id -u)" -f '(^|/)(\.)?fcitx5(-wrapped)?( |$)' >/dev/null 2>&1; then
              return 0
            fi
            # pgrep cannot see host processes inside a PID namespace (containers,
            # sandboxes, some service launchers). Fall back to the D-Bus probe.
            if command -v fcitx5-remote >/dev/null 2>&1; then
              fcitx5-remote -n >/dev/null 2>&1
              return $?
            fi
            return 1
          }

          wps_im_from_session() {
            case "''${XMODIFIERS:-}" in
              *@im=fcitx*) printf '%s\n' fcitx; return 0 ;;
              *@im=ibus*) printf '%s\n' ibus; return 0 ;;
            esac
            case "''${INPUT_METHOD:-}" in
              fcitx|fcitx5) printf '%s\n' fcitx; return 0 ;;
              ibus) printf '%s\n' ibus; return 0 ;;
            esac
            case "''${GTK_IM_MODULE:-}" in
              fcitx|fcitx5) printf '%s\n' fcitx; return 0 ;;
              ibus) printf '%s\n' ibus; return 0 ;;
            esac
            return 0
          }

          WPS_FCITX5_RUNNING=0
          if wps_fcitx5_running; then
            WPS_FCITX5_RUNNING=1
          fi
          WPS_SESSION_IM="$(wps_im_from_session)"

          case "''${QT_IM_MODULE:-}" in
            fcitx|fcitx5)
              # Prefer the fcitx5 key when the daemon is fcitx5; both keys load the
              # same bundled plugin.
              if [ "$WPS_FCITX5_RUNNING" = 1 ]; then
                export QT_IM_MODULE="fcitx5"
              fi
              ;;
            ""|wayland)
              if [ -n "$WPS_SESSION_IM" ]; then
                case "$WPS_SESSION_IM" in
                  fcitx)
                    if [ "$WPS_FCITX5_RUNNING" = 1 ]; then
                      export QT_IM_MODULE="fcitx5"
                    else
                      export QT_IM_MODULE="fcitx"
                    fi
                    ;;
                  ibus)
                    export QT_IM_MODULE="ibus"
                    ;;
                esac
              elif [ "$WPS_FCITX5_RUNNING" = 1 ]; then
                # Session environment missing XMODIFIERS (e.g. launched from a service):
                # fcitx5 is running, so use it instead of Qt's compose fallback.
                export QT_IM_MODULE="fcitx5"
              fi
              ;;
          esac

          case "''${GTK_IM_MODULE:-}" in
            ""|wayland)
              case "''${QT_IM_MODULE:-}" in
                fcitx|fcitx5) export GTK_IM_MODULE="fcitx" ;;
                ibus) export GTK_IM_MODULE="ibus" ;;
              esac
              ;;
          esac

          # WPS bundles its own Qt plugins; do not mix host Qt6 plugin dirs in.
          export QT_QPA_PLATFORM_PLUGIN_PATH="$WPS_OPT/qt/plugins/platforms"
          export QT_PLUGIN_PATH="$WPS_OPT/qt/plugins"

          # Chromium Embedded Framework runtime variables
          export CEF_PATH="$CEF_DIR"
          export CHROMIUM_DISABLE_SANDBOX=1
          export QTWEBENGINE_DISABLE_SANDBOX=1

          export PATH="$APPDIR/usr/bin:$PATH"

          # Assemble dynamic linker search paths
          INTERNAL_LIBS="$CEF_DIR:$WPS_OPT:$WPS_OPT/qt/plugins/platforms:$WPS_OPT/hardware"
          # Fallback for NixOS sessions that did not import nix-ld's
          # NIX_LD_LIBRARY_PATH variable (harmless on FHS systems).
          if [ -z "''${NIX_LD_LIBRARY_PATH:-}" ] && [ -d /run/current-system/sw/share/nix-ld/lib ]; then
            export NIX_LD_LIBRARY_PATH=/run/current-system/sw/share/nix-ld/lib
          fi
          if [ -n "''${NIX_LD_LIBRARY_PATH:-}" ]; then
            export LD_LIBRARY_PATH="$INTERNAL_LIBS:$NIX_LD_LIBRARY_PATH''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
          else
            export LD_LIBRARY_PATH="$INTERNAL_LIBS''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
          fi

          export XDG_DATA_DIRS="$APPDIR/usr/share:''${XDG_DATA_DIRS:-/usr/local/share:/usr/share}"

          TARGET=""
          case "$INVOKED_NAME" in
            et|wpp|wpspdf|wps)
              TARGET="$APPDIR/usr/bin/$INVOKED_NAME"
              ;;
            *)
              case "''${1:-}" in
                et|wpp|wpspdf|wps)
                  TARGET="$APPDIR/usr/bin/$1"
                  shift
                  ;;
                *)
                  TARGET="$APPDIR/usr/bin/wps"
                  ;;
              esac
              ;;
          esac

          wps_cleanup() {
            for p in /proc/[0-9]*; do
              [ -r "$p/exe" ] || continue
              wps_exe="$(readlink "$p/exe" 2>/dev/null)" || continue
              case "$wps_exe" in
                "$APPDIR"/*)
                  kill -KILL "''${p#/proc/}" 2>/dev/null || true
                  ;;
              esac
            done
          }

          "$TARGET" --no-sandbox --disable-gpu-sandbox "$@" &
          WPS_PID=$!

          wps_on_signal() {
            kill -TERM "$WPS_PID" 2>/dev/null || true
          }
          trap wps_on_signal TERM INT HUP

          WPS_STATUS=0
          while :; do
            wait "$WPS_PID"
            WPS_STATUS=$?
            kill -0 "$WPS_PID" 2>/dev/null || break
          done

          # The main WPS process has exited. Terminate the detached cloud-sync
          # daemon (wpscloudsvr) and any leftover helpers immediately, while
          # the AppImage is still mounted. Otherwise the runtime unmounts the
          # squashfs underneath them and they die with SIGBUS (crash reports
          # on exit). SIGKILL also avoids WPS's own throwing exit handlers in
          # its CEF helpers.
          wps_i=0
          while [ "$wps_i" -lt 25 ]; do
            wps_cleanup
            wps_remaining=0
            for p in /proc/[0-9]*; do
              [ -r "$p/exe" ] || continue
              wps_exe="$(readlink "$p/exe" 2>/dev/null)" || continue
              case "$wps_exe" in "$APPDIR"/*) wps_remaining=1 ;; esac
            done
            [ "$wps_remaining" = 0 ] && break
            sleep 0.2
            wps_i=$((wps_i + 1))
          done
          exit "$WPS_STATUS"
          EOF
          chmod 0755 AppDir/AppRun

          # 6. Package AppImage using appimagetool
          install -m755 ${appimagetool} ./appimagetool

          mkdir -p "$out"
          FINAL_APPIMAGE="$out/WPS-Office-CN-${wpsConfig.version}-x86_64.AppImage"

          ARCH=x86_64 ./appimagetool --appimage-extract-and-run \
            --runtime-file "${appimageRuntime}" \
            -u "gh-releases-zsync|laishulu|wps-office-cn-appimage|latest|*x86_64.AppImage.zsync" \
            AppDir "$FINAL_APPIMAGE"

          cd "$out"
          zsyncmake -u "$(basename "$FINAL_APPIMAGE")" "$FINAL_APPIMAGE"
          runHook postInstall
        '';

        meta = with pkgs.lib; {
          description = "Standalone native FHS AppImage of Kingsoft WPS Office CN";
          homepage = "https://linux.wps.cn";
          platforms = [ "x86_64-linux" ];
          license = licenses.unfree;
        };
      };
    in
    {
      packages.${system} = {
        default = appimage;
        inherit appimage;
      };
    };
}

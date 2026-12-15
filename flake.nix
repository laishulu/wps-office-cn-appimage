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
        version = "12.1.2.29183";
        url = "https://wps-linux-personal.wpscdn.cn/wps/download/ep/Linux2023/29183/wps-office_12.1.2.29183.AK.preread.sw.Personal_806791_amd64.deb";
        hash = "sha256-d/+9wb52yDThhTwn/5Bj5J1dOx8wsgbXhXYbW/VgyDs=";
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

          # WPS bundles Qt 5.12 with only xcb/skia platform plugins, so it has
          # to run through X11 / XWayland. Allow an explicit override for
          # future WPS versions that ship a Wayland platform plugin.
          WPS_QPA="''${WPS_QPA_PLATFORM:-xcb}"
          export QT_QPA_PLATFORM="$WPS_QPA"
          if [ "$WPS_QPA" = "xcb" ]; then
            export GDK_BACKEND="x11"
            # WPS otherwise probes (and fails to load) the missing Wayland
            # platform plugin in the main process and its helpers.
            export XDG_SESSION_TYPE="x11"
            unset WAYLAND_DISPLAY
          fi

          # HiDPI: WPS's themed UI ignores QT_SCALE_FACTOR and follows Qt's
          # logical DPI instead. On XWayland desktops that leave windows
          # unscaled (e.g. Hyprland xwayland:force_zero_scaling=true), raise
          # QT_FONT_DPI to 96 * scale. Prefer the compositor's actual scale
          # for the focused monitor (GDK_SCALE is only a fallback), so a
          # normal 1x monitor keeps WPS's default DPI.
          if [ -z "''${QT_FONT_DPI:-}" ]; then
            WPS_SCALE_VALUE="''${WPS_SCALE:-}"
            WPS_SCALE_RESOLVED=""
            if [ -z "$WPS_SCALE_VALUE" ] && [ -n "''${HYPRLAND_INSTANCE_SIGNATURE:-}" ] && command -v hyprctl >/dev/null 2>&1; then
              if hyprctl getoption xwayland:force_zero_scaling 2>/dev/null | grep -q 'bool: true'; then
                WPS_MONITOR_SCALE="$(hyprctl monitors -j 2>/dev/null | awk '/"scale":/ { s=$0; gsub(/[^0-9.]/, "", s) } /"focused": true/ { print s; exit }')"
                if [ -n "$WPS_MONITOR_SCALE" ]; then
                  WPS_SCALE_VALUE="$WPS_MONITOR_SCALE"
                  case "$WPS_SCALE_VALUE" in ""|0|0.*|1|1.0*) WPS_SCALE_VALUE="" ;; esac
                  WPS_SCALE_RESOLVED=1
                fi
              else
                # Compositor scales XWayland windows itself in this mode.
                WPS_SCALE_RESOLVED=1
              fi
            fi
            if [ -z "$WPS_SCALE_VALUE" ] && [ -z "$WPS_SCALE_RESOLVED" ]; then
              case "''${GDK_SCALE:-}" in
                ""|0|1|*[!0-9.]*) ;;
                *) WPS_SCALE_VALUE="$GDK_SCALE" ;;
              esac
            fi
            if [ -n "$WPS_SCALE_VALUE" ]; then
              export QT_FONT_DPI="$(awk -v s="$WPS_SCALE_VALUE" 'BEGIN { printf "%d", 96 * s + 0.5 }')"
            fi
          fi

          # Input method: WPS bundles fcitx/ibus Qt plugins but only loads one
          # when QT_IM_MODULE is set. NixOS's fcitx5 waylandFrontend module
          # intentionally leaves QT_IM_MODULE unset (Wayland text-input is
          # used there), so derive the X11/XWayland IM from XMODIFIERS.
          wps_im_from_xmodifiers() {
            case "''${XMODIFIERS:-}" in
              *@im=fcitx*) printf '%s\n' fcitx ;;
              *@im=ibus*) printf '%s\n' ibus ;;
            esac
          }
          WPS_IM="$(wps_im_from_xmodifiers)"
          if [ -z "$WPS_IM" ]; then
            case "''${GTK_IM_MODULE:-}" in
              fcitx|ibus) WPS_IM="$GTK_IM_MODULE" ;;
            esac
          fi
          case "''${QT_IM_MODULE:-}" in
            ""|wayland) [ -n "$WPS_IM" ] && export QT_IM_MODULE="$WPS_IM" ;;
          esac
          case "''${GTK_IM_MODULE:-}" in
            ""|wayland) [ -n "$WPS_IM" ] && export GTK_IM_MODULE="$WPS_IM" ;;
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

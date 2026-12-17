# wps-office-cn-appimage

将 WPS Office（CN）Linux 版官方 deb 重新打包为单文件 AppImage 的 Nix flake 项目。

本项目不改 WPS 闭源程序本身，只在打包层与启动器（`AppRun`）层做兼容处理：移除与宿主冲突的旧库、修补 CEF 依赖、修复退出后的残留进程崩溃，并针对 XWayland / 高分屏 / fcitx5 增加启动器逻辑。

## 特性

- **XWayland 优先的平台选择**：WPS 当前自带的 Qt 5.12 只有 `xcb` / `skia` 平台插件，因此默认走 X11 / XWayland；启动器仍保留 `WPS_QPA_PLATFORM` 覆盖入口，并会在 WPS 未来自带 `libqwayland-generic.so` 且 Wayland socket 可用时自动尝试原生 Wayland。
- **高分屏（XWayland）**：Hyprland 开启 `xwayland:force_zero_scaling = true` 时，启动器读取当前聚焦显示器的 `scale`，设置 `QT_FONT_DPI = 96 * scale`。WPS 的主题界面按 Qt logical DPI 缩放，内嵌 CEF 也按 `logicalDotsPerInch / 96` 传入 `--force-device-scale-factor`，因此 `QT_FONT_DPI` 能同时放大 WPS 界面和网页内容。其他会自行缩放 XWayland 的 Wayland 合成器不设置，避免二次放大。
- **fcitx5 / fcitx4 输入法**：WPS 自带 fcitx Qt 插件（元数据同时注册 `fcitx` 与 `fcitx5` key，并支持 fcitx5 的 portal 接口），启动器按会话变量与当前用户的 fcitx5 进程自动选择 `QT_IM_MODULE=fcitx5`、`fcitx` 或 `ibus`，并保留显式设置。
- **适合 NixOS**：补齐 `nix-ld` 库目录回退、`XDG_CONFIG_HOME` 处理，并把 WPS 自带插件目录与宿主 Qt 插件隔离。
- **退出清理**：主进程退出后清理 `wpscloudsvr` 等后台 WPS 进程，避免 AppImage 卸载 squashfs 后进程因 SIGBUS 生成崩溃报告。
- **可覆盖**：支持 `WPS_UI_SCALE`、`WPS_QPA_PLATFORM` 等环境变量，也可直接使用标准的 `QT_FONT_DPI` / `QT_IM_MODULE`。

## 构建

需要支持 flakes 的 Nix：

```sh
nix build .#appimage
```

产物：

- `result/WPS-Office-CN-<version>-x86_64.AppImage`
- `result/WPS-Office-CN-<version>-x86_64.AppImage.zsync`

flake 内已设置 `config.allowUnfree = true`。

`./update.sh` 会从 AUR `wps-office-cn` 的 PKGBUILD 解析最新 deb 版本、URL 与哈希，同时更新 `appimagetool` 与 AppImage runtime 的哈希，并写入 `version.txt`、`latest.txt`。

## 使用

```sh
chmod +x result/WPS-Office-CN-*.AppImage
./result/WPS-Office-CN-*.AppImage
```

常用覆盖：

```sh
# 强制走 XWayland（当前默认；遇到原生 Wayland 兼容问题时也可显式指定）
WPS_QPA_PLATFORM=xcb ./result/WPS-Office-CN-*.AppImage

# 仅对 XWayland 路径覆盖缩放（多屏 / 分数缩放调试）
WPS_UI_SCALE=1.5 ./result/WPS-Office-CN-*.AppImage
WPS_UI_SCALE=off ./result/WPS-Office-CN-*.AppImage

# 直接指定 Qt 字体 DPI（WPS 实际生效的缩放入口）
QT_FONT_DPI=144 ./result/WPS-Office-CN-*.AppImage
```

也可以通过桌面入口的 `Exec=` 或环境变量文件传入上述变量。

## 环境变量

| 变量 | 取值 | 说明 |
| --- | --- | --- |
| `WPS_QPA_PLATFORM` | `auto`（默认）、`wayland`、`xcb` | `auto` 仅在 Wayland socket 可用且内置 Qt Wayland 插件存在时使用原生 Wayland，否则走 xcb。显式 `wayland` 但缺少内置插件时会告警并回退 xcb。也尊重外部的 `QT_QPA_PLATFORM=wayland\|xcb`（`WPS_QPA_PLATFORM` 优先）。 |
| `WPS_UI_SCALE` | 数字（如 `1.5`）、`auto`、`off`、`0` | 仅 xcb 路径生效；非空值优先于自动检测。`off`/`0` 关闭自动缩放，`auto` 走合成器检测。原生 Wayland 下忽略。旧名称 `WPS_SCALE` 仍兼容（`WPS_UI_SCALE` 优先）。 |
| `QT_FONT_DPI`、`QT_SCALE_FACTOR`、`QT_SCREEN_SCALE_FACTORS`、`QT_AUTO_SCREEN_SCALE_FACTOR` | — | 若已在外部设置，启动器不再自动设置或覆盖 `QT_FONT_DPI`。注意 WPS 主题界面实际跟随的是 logical DPI（`QT_FONT_DPI`），`QT_SCALE_FACTOR` 对主题界面基本无效；把它设上主要表示“由用户自行接管缩放”。 |
| `QT_IM_MODULE` | `fcitx5`、`fcitx`、`ibus` 等 | 显式设置（如 `ibus`）会保留；`fcitx`/`fcitx5` 在检测到 fcitx5 运行时会规范为 `fcitx5`。未设置或为 `wayland` 时按 `XMODIFIERS` / `INPUT_METHOD` / `GTK_IM_MODULE` 与 fcitx5 运行状态自动选择。 |
| `XMODIFIERS`、`INPUT_METHOD`、`GTK_IM_MODULE` | — | 自动推断输入法的输入来源。`GTK_IM_MODULE` 未设置或为 `wayland` 时会被规范为 `fcitx` 或 `ibus`。 |
| `GDK_SCALE` | 数字 | 仅在纯 X11 会话（或 Hyprland 无法读取显示器 scale 时）作为回退缩放来源；其他 Wayland 合成器不会使用，避免与合成器缩放叠加。 |

## HiDPI 说明

WPS 自带的 Qt 5.12.12 经过改名（库名带 `Kso` 后缀、命名空间为 `kso_qt`），并且**把缩放建立在自己的 logical DPI 上**：

- 主题界面通过 `kso_qt::QStyleHelper::dpiScaled()` 等按 logical DPI 计算尺寸与字体；
- 内嵌 CEF 启动参数里会加入 `--force-device-scale-factor=<logicalDotsPerInch / 96>`；
- WPS 自身启动时还会 `unsetenv("QT_SCREEN_SCALE_FACTORS")`，因此 `QT_SCALE_FACTOR` / `QT_SCREEN_SCALE_FACTORS` 不是可靠的缩放入口。

所以本项目的做法是：**在需要应用侧缩放的 XWayland 场景设置 `QT_FONT_DPI = 96 * scale`**，让 Qt 的 logical DPI 变化同时驱动 WPS UI 与 CEF。不同桌面下的处理如下：

| 环境 | 谁负责缩放 XWayland 窗口 | 启动器行为 |
| --- | --- | --- |
| Hyprland + `xwayland:force_zero_scaling = true` | 合成器不缩放 | 读取聚焦显示器 `scale`，设置 `QT_FONT_DPI = 96 * scale` |
| Hyprland + `xwayland:force_zero_scaling = false` | Hyprland 缩放 | 不设置，避免双重放大 |
| 其他 Wayland 合成器（GNOME / KDE / Sway 等） | 合成器一般会缩放 | 不自动设置；即使 `GDK_SCALE` 有值也不使用，避免双重放大 |
| 纯 X11 | 无合成器缩放 | 若 `GDK_SCALE > 1` 则据此设置 `QT_FONT_DPI`；否则由 WPS 自己读取 Qt / Xft DPI |
| 原生 Wayland（未来 WPS 自带插件时） | 合成器按输出缩放 | 不设置任何缩放变量 |

实现要点：

- **在改写 `WAYLAND_DISPLAY` / `XDG_SESSION_TYPE` 之前完成会话与缩放检测**，否则 Wayland 会话会被误判成纯 X11。
- 自动缩放时使用 `hyprctl monitors` 中聚焦显示器的 scale，仅在读取失败时回退 `GDK_SCALE`。
- 分数缩放会换算为整数 DPI（`1.25 → 120`、`1.5 → 144`、`2 → 192`）；WPS 的 `dpiScaled` 按 `dpi / 96` 计算，不需要额外设置 `QT_SCALE_FACTOR_ROUNDING_POLICY`。
- 如果用户显式设置了 `QT_FONT_DPI` / `QT_SCALE_FACTOR` / `QT_SCREEN_SCALE_FACTORS` / `QT_AUTO_SCREEN_SCALE_FACTOR`，启动器完全跳过自动缩放。
- 从 1x 切换到高缩放后，旧配置里可能保存过超大逻辑窗口尺寸，首次调整或最大化一次即可。

## fcitx5 说明

WPS 自己的 Qt 插件目录 `office6/qt/plugins/platforminputcontexts/` 中已经带有：

- `libfcitxplatforminputcontextplugin.so`：基于 fcitx-qt5，元数据注册了 **`fcitx` 与 `fcitx5`** 两个 key，`create()` 也同时接受二者；
- 它既支持 fcitx4 的 `org.fcitx.Fcitx.InputMethod`，也内置了对 fcitx5 的支持（`org.freedesktop.portal.Fcitx` → `/org/freedesktop/portal/inputmethod` 的 `org.fcitx.Fcitx.InputMethod1` 接口）。

现代 fcitx5（5.1.x）同时提供 `org.fcitx.Fcitx5`、`org.fcitx.Fcitx-<display>` 与 `org.freedesktop.portal.Fcitx`，所以**不需要像只带 fcitx4 插件的应用那样额外打包 `fcitx5-qt`，也不存在 fcitx4 / fcitx5 key 冲突**：目录里只有这一个 fcitx 插件，两个 key 都指向它。

启动器的选择逻辑：

1. 用 `pgrep -u <uid> -f '(^|/)(\.)?fcitx5(-wrapped)?( |$)'` 检测当前用户是否运行 fcitx5（兼容 Nix 的 `.fcitx5-wrapped` 等包装进程名）；`pgrep` 不可用、未匹配到或处于 PID namespace 隔离环境时，再通过 `fcitx5-remote -n` 的 D-Bus 探测回退。
2. `QT_IM_MODULE` 已显式为 `fcitx` / `fcitx5` 时，若 fcitx5 在运行则规范为 `fcitx5`；显式 `ibus` 等不改写。
3. `QT_IM_MODULE` 未设置或为 `wayland` 时，从 `XMODIFIERS`、`INPUT_METHOD`、`GTK_IM_MODULE` 推断；fcitx 系在 fcitx5 运行时用 `fcitx5`，否则用 `fcitx`；都没有提示但 fcitx5 在运行时也直接用 `fcitx5`，避免 Qt 回退到 compose。
4. `GTK_IM_MODULE` 未设置或为 `wayland` 时，按最终输入法设为 `fcitx` 或 `ibus`。

`QT_IM_MODULE` 必须在 WPS 创建 `QApplication` / 输入上下文之前生效；这些设置都在 `AppRun` 中、启动主进程前完成。

### 让候选窗跟随缩放（`Xft.dpi`）

与自带 `fcitx5-qt` 插件的应用不同，**WPS 自带的 fcitx 插件不支持 client-side UI**：它不声明 `ClientSideInputPanel` 能力，候选窗/预编辑窗口由 fcitx5 的 classicui 进程自己绘制。因此：

- `FCITX_X11_USE_CLIENT_SIDE_UI=1` 对 WPS **不起作用**（这个变量只影响声明了 client-side UI 能力的客户端）；
- XWayland 下 fcitx5 classicui 的 `PerScreenDPI` 选项会被强制禁用，它读取 X server 根窗口资源里的 `Xft.dpi` 作为候选窗字体/窗口缩放依据。

在 Hyprland `force_zero_scaling = true` 的 XWayland 场景，让候选窗与 WPS 一起放大，需要为 X server 设置与缩放一致的 `Xft.dpi`：

```sh
# ~/.Xresources
Xft.dpi: 192
```

```ini
# hyprland.conf（或其它会话启动脚本）
exec-once = xrdb -merge ~/.Xresources
```

然后**重启 fcitx5 与 WPS**。`Xft.dpi` 同时会让其他读取 Qt/Xft DPI 的 X11 应用看到正确逻辑 DPI；本项目在 XWayland 路径仍会设置同值的 `QT_FONT_DPI`，`QT_FONT_DPI` 会覆盖 Qt 的 logical DPI，因此二者同值不会叠加。

验证：

```sh
xrdb -query | grep -i Xft.dpi
# fcitx5 的候选窗应随 Xft.dpi 放大；若仍偏小，确认已重启 fcitx5
```

如需只在单个应用上调试缩放，也可以临时调整 fcitx5 classicui 主题字体或系统级 DPI；不要把 `FCITX_X11_USE_CLIENT_SIDE_UI` 当作 WPS 候选窗缩放的开关。

## 验证与排查

```sh
# 查看 WPS 进程实际拿到的环境（不要只看终端里的 env）
tr '\0' '\n' < /proc/<PID>/environ | grep -E '^(QT_FONT_DPI|QT_SCALE_FACTOR|QT_QPA_PLATFORM|QT_IM_MODULE|GTK_IM_MODULE|XDG_SESSION_TYPE|WAYLAND_DISPLAY)'

# 看实际加载的 Qt 平台/输入法插件（WPS 可能吞掉 QT_DEBUG_PLUGINS 的输出）
LD_DEBUG=libs ./result/WPS-Office-CN-*.AppImage 2>&1 | grep -E 'calling init:.*(platforms|platforminputcontexts)'
# 或
strace -f -e trace=openat ./result/WPS-Office-CN-*.AppImage 2>&1 | grep -E 'platforminputcontexts|libfcitx'

# Hyprland 下查看窗口是否为 XWayland 以及尺寸
hyprctl clients -j | python3 -c 'import json,sys; [print(c["class"], c["size"], "xwayland=", c["xwayland"]) for c in json.load(sys.stdin)]'

# fcitx5 与 portal / fcitx4 兼容服务
pgrep -u "$(id -u)" -af fcitx5
fcitx5-remote -n
busctl --user list | grep -E 'org\.fcitx\.Fcitx5|org\.fcitx\.Fcitx-|org\.freedesktop\.portal\.Fcitx'
```

WPS 界面的中文输入最终仍需在真实文档输入框与网页/云文档输入框中人工验收（能打字、能选词、能删除组合串）；环境变量与插件加载成功只证明到框架层。

## 项目结构

| 路径 | 说明 |
| --- | --- |
| `flake.nix` | Nix 构建定义、AppImage 打包与 `AppRun` 生成 |
| `update.sh` | 同步 WPS deb / `appimagetool` / runtime 版本与哈希 |
| `version.txt`、`latest.txt` | 当前版本号与最近更新时间 |
| `.github/workflows/` | 定时构建（`cron.yml`）与 tag 构建发布（`tag.yml`）工作流 |
| `README.md` | 本项目说明 |

## 已知限制

- WPS 当前只内置 `xcb` / `skia` 平台插件，无法原生 Wayland 运行；未来版本自带 Wayland 插件后启动器会自动尝试。
- 多显示器混合缩放下，XWayland 路径使用启动时聚焦显示器的单一 scale；原生 Wayland 无此限制。
- WPS 自带的 fcitx 插件不支持 client-side UI，候选窗缩放依赖系统 `Xft.dpi` 配置，无法仅靠 AppImage 内环境变量完成。
- XWayland 下 `QT_SCALE_FACTOR` / `QT_SCREEN_SCALE_FACTORS` 不是 WPS 主题界面的有效缩放入口；请使用 `QT_FONT_DPI` 或 `WPS_UI_SCALE`。
- WPS 本体为闭源软件，真实中文输入、CEF 网页渲染与打印等功能仍需人工验收。

## 第三方与许可

- WPS Office 本体为金山办公的闭源软件，其使用受 WPS Office 许可约束。
- 本项目仅包含打包脚本与启动器逻辑；不额外分发系统 fcitx5 组件。

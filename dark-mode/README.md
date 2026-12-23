# SketchUp Dark Mode (Wine fork)

Fork of [jakubix30/sketchup-dark-mode](https://github.com/jakubix30/sketchup-dark-mode)
(MIT, upstream commit `65d042d`, v1.1.4) that runs on SketchUp 2027 under Wine
and adds a second color theme.

The extension calls the public Qt 6 API already loaded in SketchUp
(`QApplication::setPalette` and `setStyleSheet`) through Ruby `Fiddle`. It only
changes in-memory styling and the model's rendering options. No executable or
DLL is changed.

## Changes from upstream

- **Removed `vcb_styler.rb`.** It rewrote one byte of `SketchUp.exe` code in
  memory (`VirtualProtect`), and its byte pattern belongs to older builds.
- **Wine:** the DWM title bar call is skipped, because Wine or the Linux
  compositor draws the title bar.
- **Themes:** `Default` is the upstream palette. `Graphite` maps each
  upstream color to the Graphite V3 palette (see
  `sketchup_dark_mode/themes.rb`). Choose it in *Extensions > Dark Mode >
  Settings*, under *Dark theme*. The setting is saved as `theme` in
  `sketchup_dark_mode_config.json`. An unknown value falls back to `Default`.
- **Saved files keep their own style:** the original viewport colors are put
  back before each save and the dark ones are applied again after it.
- **Fast theme switch:** the stylesheet is cleared before a new one is
  applied. Under Wine a switch took ~20 s and now takes ~0.6 s.
- **Tray headers:** the expand arrow keeps its own icon on a light chip. The
  close icon is drawn with `image:`, not `qproperty-icon`, so light mode gets
  the original icons back without a restart.
- Neutral status bar instead of accent blue. Portuguese strings were added.

## Install

Copy `sketchup_dark_mode.rb` and the `sketchup_dark_mode/` folder into the
SketchUp `Plugins` folder:

```
%APPDATA%\SketchUp\SketchUp 2027\SketchUp\Plugins
```

Dark mode starts **off**. Turn it on with *Extensions > Dark Mode > Toggle Dark
Mode*.

## Uninstall

Close SketchUp. Then delete `sketchup_dark_mode.rb` and `sketchup_dark_mode/`
from `Plugins`, and delete `sketchup_dark_mode_config.json` and
`sketchup_dark_mode.log` from the folder above `Plugins`.

## SketchUp 2027 notes

- Tray headers use light chevrons per state (`#arrow_` is a checkable
  `QToolButton`), drawn with `image:` so light mode gets its own icons back.
- KDDockWidgets 2.x widgets are named `KDDockWidgets::QtWidgets::*`
  (`KDDockWidgets--QtWidgets--*` in QSS); every upstream 1.x selector has a 2.x
  twin.
- Tooltips (`CQtToolTipWidget`) follow the QToolTip palette, so
  `style_tooltips` is on by default.
- Viewport: dark sky gradient and a distinct ground instead of a single color.
- Disabled text was raised to at least 4.5:1 contrast.
- Tray titles (`SketchUpTitleBarWidget`) paint with the widget's own
  `WindowText` and ignore the QSS `color`, so the extension sets that palette
  role after every stylesheet pass (about 0.1 s).
- Under Wine, dark mode sets `Qt::AA_DontUseNativeDialogs`, so Open, Save and
  `UI.openpanel`/`UI.savepanel` use Qt's own file dialog, which follows the
  theme. Light mode returns to the native dialog. Turn it off with
  `"style_file_dialogs": false` in the config file.

## Known limits

- These parts draw their own colors, so neither the stylesheet nor the
  palette reaches them:
  - the document tab (`SketchUpTabBarWidget`) background stays white; its text
    follows the palette and stays readable;
  - the Extension Manager (Qt Quick, colors set inside SketchUp's QML) stays
    light;
  - the material and folder tiles in the Materials browser stay white.
- With `style_file_dialogs` off, Open and Save are Wine `comdlg32` dialogs,
  which are light and classic.
- The compositor draws the window title bars.
- Axis colors are fixed by SketchUp. Faces keep the model's own material
  colors.

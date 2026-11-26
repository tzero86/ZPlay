# lib/dpad: origin and licence

This directory is the root D-pad / remote navigation layer of **VyseTV** by **Ayman** (GPL-3.0),
ported into ZPlay (GPL-3.0). VyseTV's own comments say "upstream" where they mean **Plezy**
(edde746, GPL-3.0), from which parts of the layer derive; read "upstream" in these files that way,
not as PlayTorrio.

ZPlay's changes to the ported files are small and marked: `dpad_platform.dart` and `dpad_host.dart`
are ZPlay additions; `dpad_root.dart` gains `_scrollForMore`; `focus_theme.dart` takes the ring
colour from the theme; `focusable_wrapper.dart` looks up its scope without a dependency.
